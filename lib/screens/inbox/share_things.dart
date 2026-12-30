import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/grid_search.dart';
import '../../services/grid_tables.dart';
import '../../services/inbox_service.dart';
import '../../services/news_service.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/parts/parts.dart';
import '../daily_reports/chat/chat_composer.dart' show ChatShare, ShareChoice;
import '../daily_reports/chat/chat_shared_card.dart';
import '../daily_reports/chat/chat_style.dart';
import '../daily_reports/chat/forward_dialog.dart' show pickChat;
import '../daily_reports/report_editor.dart' show reportSnack;
import '../revenue/revenue_screen.dart' show payerOf;
import 'pick_things.dart';

// ---- What's shared, as its card ---------------------------------------------
// (The online database makes the card each reader sees; these are what is
// shown until the message has gone.)

SharedCard _card(SharedKind kind, String link, Map<String, Object?> facts) =>
    SharedCard({'link': link, 'kind': kind.name, 'ok': true, ...facts});

String _date(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

SharedCard taskCard(ActivityReport t) =>
    _card(SharedKind.task, AppLink.task(t.id!).url, {
      'title': t.description,
      'status': t.status.code,
      'review': t.review.code,
      if (t.dueDate case final due?) 'due': _date(due),
      'who': t.userName,
    });

SharedCard recordCard(int table, String tableName, String rec, String name) =>
    _card(SharedKind.table, AppLink.record(table, rec).url, {
      'title': name,
      'about': tableName,
    });

SharedCard tableCard(int id, String name, [String about = '']) => _card(
  SharedKind.table,
  AppLink.table(id).url,
  {'title': name, 'about': about},
);

SharedCard studentCard(Student s) =>
    _card(SharedKind.student, AppLink(LinkKind.student, s.id).url, {
      'title': s.name,
      'status': s.status,
      'about': s.department,
      'who': s.contactName,
    });

SharedCard clientCard(String student) => _card(
  SharedKind.client,
  AppLink(LinkKind.client, student.trim()).url,
  {'title': student.trim()},
);

SharedCard newsCard(NewsArticle a) =>
    _card(SharedKind.news, 'sahub://news/${a.id}', {
      'title': a.title,
      'about': a.summary,
      'who': a.source,
      'url': '${a.url}',
      'at': a.publishedAt.toUtc().toIso8601String(),
    });

SharedCard revenueCard(DateTime from, DateTime to) => _card(
  SharedKind.revenue,
  'sahub://revenue/${_date(from)}/${_date(to)}',
  {'from': _date(from), 'to': _date(to)},
);

SharedCard pageCard(AppTab tab) =>
    _card(SharedKind.page, AppLink.page(tab).url, const {});

SharedCard paymentCard(RevenueEntry e) =>
    _card(SharedKind.payment, AppLink.payment(e.id).url, {
      'title': e.note,
      'about': e.purpose,
      'cents': e.amountCents,
      'date': _date(e.date),
      'at': e.createdAt.toIso8601String(),
    });

// ---- Choosing something to share --------------------------------------------

/// What this person can put with a message: only from pages they have. Each
/// opens the same window, where the others are a press away.
ChatShare chatShare(ProviderContainer container) {
  final kinds = _kinds(container);
  Future<SharedCard?> ask(BuildContext context, String id) async =>
      (await pickThings<SharedCard>(
        context,
        title: 'Share',
        hint: 'Search',
        keys: 'share',
        describe: describeReportError,
        load: (_) async => const [],
        tabs: [for (final k in kinds) k.tab],
        tab: id,
      ))?.firstOrNull;
  return ChatShare([
    for (final k in kinds)
      ShareChoice(
        id: k.tab.id,
        icon: k.icon,
        tone: k.tone,
        label: k.tab.label,
        ask: (context) => ask(context, k.tab.id),
      ),
  ]);
}

typedef _Kind = ({IconData icon, Tone tone, PickTab<SharedCard> tab});

bool _fits(String text, String words) =>
    text.toLowerCase().contains(words.toLowerCase());

List<_Kind> _kinds(ProviderContainer container) {
  final tabs = container.read(availableAppTabsProvider);
  return [
    if (tabs.contains(AppTab.dailyReports))
      (
        icon: AppIcons.task,
        tone: Tone.blue,
        tab: PickTab(
          id: 'task',
          label: 'Task',
          hint: 'Search tasks by title, person or number',
          load: (words) => _tasks(container, words),
        ),
      ),
    if (tabs.contains(AppTab.tables))
      (
        icon: AppIcons.table,
        tone: Tone.green,
        tab: PickTab(
          id: 'record',
          label: 'Airtable',
          hint: 'Search a name, phone number or email',
          describe: describeGridError,
          load: (words) => _records(container, words),
        ),
      ),
    if (container.read(seesTransactionsProvider))
      (
        icon: AppIcons.payment,
        tone: Tone.amber,
        tab: PickTab(
          id: 'revenue',
          label: 'Revenue',
          hint: 'Search a payer, M-Pesa code or amount',
          load: (words) async => _revenue(container, words),
        ),
      ),
    if (tabs.contains(AppTab.news))
      (
        icon: Icons.newspaper_outlined,
        tone: Tone.purple,
        tab: PickTab(
          id: 'news',
          label: 'News',
          hint: 'Search news',
          describe: newsErrorMessage,
          load: (words) async => [
            (
              '',
              [
                for (final a
                    in (await container
                            .read(newsServiceProvider)
                            .list(NewsQuery(text: words)))
                        .items)
                  PickRow(
                    newsCard(a),
                    id: '${a.id}',
                    title: a.title,
                    second: [
                      a.source,
                      DateFormat('d MMM').format(a.publishedAt),
                    ].where((x) => x.isNotEmpty).join(' · '),
                    leading: const PickIcon(
                      Icons.newspaper_outlined,
                      Tone.purple,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    (
      icon: AppIcons.allPages,
      tone: Tone.neutral,
      tab: PickTab(
        id: 'page',
        label: 'Page',
        hint: 'Search pages',
        load: (words) async => [
          (
            '',
            [
              for (final e in container.read(menuEntriesProvider))
                if (e.page != MenuPage.inbox && _fits(e.label, words))
                  PickRow(
                    pageCard(e.lead),
                    id: e.lead.name,
                    title: e.label,
                    leading: PickIcon(e.icon, Tone.neutral),
                  ),
            ],
          ),
        ],
      ),
    ),
  ];
}

Future<List<PickGroup<SharedCard>>> _tasks(
  ProviderContainer container,
  String words,
) async {
  final found = await container
      .read(dailyReportsProvider)
      .list(ReportFilter(search: words, openOnly: words.isEmpty, limit: 40));
  return [
    (
      words.isEmpty ? 'Open tasks' : '',
      [
        for (final t in found)
          if (t.isSaved)
            PickRow(
              taskCard(t),
              id: '${t.id}',
              title: t.description,
              second: [
                t.ref,
                if (t.userName.isNotEmpty) t.userName,
                t.status.label,
                if (t.dueDate case final due?)
                  'Due ${DateFormat('d MMM').format(due)}',
              ].join(' · '),
              leading: const PickIcon(AppIcons.task, Tone.blue),
            ),
      ],
    ),
  ];
}

/// Records of every table, found by anything they hold; the tables
/// themselves after them. Nothing looked for: those opened last.
Future<List<PickGroup<SharedCard>>> _records(
  ProviderContainer container,
  String words,
) async {
  const icon = PickIcon(AppIcons.table, Tone.green);
  final tables = [
    for (final t in await container.read(gridTablesProvider.future))
      if (!t.archived && _fits(t.name, words))
        PickRow(
          tableCard(t.id, t.name, t.description),
          id: '${t.id}',
          title: t.name,
          second: t.description,
          leading: const PickIcon(Icons.grid_on_outlined, Tone.neutral),
        ),
  ];
  if (words.length < gridSearchLetters) {
    return [
      (
        'Opened lately',
        [
          for (final r in container.read(recentlyViewedProvider))
            if (r.link.kind == LinkKind.table)
              if (r.link.id.split('/') case [final table, final rec, ...])
                PickRow(
                  recordCard(int.parse(table), r.subtitle, rec, r.title),
                  id: '$table-$rec',
                  title: r.title,
                  second: r.subtitle,
                  leading: icon,
                ),
        ],
      ),
      ('Whole tables', tables),
    ];
  }
  final found = await container
      .read(gridServiceProvider)
      .search(words, limit: 12);
  return [
    for (final t in found)
      (
        t.total > t.records.length ? '${t.name} · ${t.total} found' : t.name,
        [
          for (final r in t.records)
            PickRow(
              recordCard(t.id, t.name, r.rec, r.name),
              id: '${t.id}-${r.rec}',
              title: r.name,
              second: r.hits
                  .where((h) => h.text.trim() != r.name)
                  .take(2)
                  .map((h) => '${h.name}: ${h.text}')
                  .join(' · '),
              leading: icon,
            ),
        ],
      ),
    ('Whole tables', tables),
  ];
}

/// Totals of a period (for those who see revenue), and single payments: the
/// latest, or found by who paid, their code or the amount.
List<PickGroup<SharedCard>> _revenue(
  ProviderContainer container,
  String words,
) {
  final repo = container.read(revenueRepositoryProvider);
  final currency = container.read(currencyProvider);
  final now = DateTime.now();
  final latest = words.isEmpty
      ? repo
            .entriesBetween(DateTime(now.year, now.month, now.day - 60), now)
            .reversed
            .take(30)
            .toList()
      : repo.search(words, limit: 60);
  PickRow<SharedCard> row(RevenueEntry e) => PickRow(
    paymentCard(e),
    id: 'payment-${e.id}',
    title: paymentName(e.note),
    second: [
      DateFormat('EEE d MMM y').format(e.date),
      if (e.isRefund) 'Refund',
      if (e.purpose.isNotEmpty) e.purpose,
      if (payerOf(e.note) != null) e.note.split(' · ').first,
    ].join(' · '),
    end: formatMoney(e.amountCents, currency),
    leading: const PickIcon(AppIcons.payment, Tone.amber),
  );
  // The last few payments, then the totals: both in sight without scrolling.
  final first = words.isEmpty ? 4 : latest.length;
  return [
    (
      words.isEmpty ? 'Latest payments' : 'Payments',
      [for (final e in latest.take(first)) row(e)],
    ),
    if (container.read(seesRevenueProvider))
      (
        'Totals',
        [
          for (final (name, from, to) in _periods(now))
            if (_fits(name, words))
              PickRow(
                revenueCard(from, to),
                id: name.toLowerCase().replaceAll(' ', '-'),
                title: name,
                second: from == to
                    ? DateFormat('EEEE d MMMM').format(from)
                    : '${DateFormat('d MMM').format(from)} to '
                          '${DateFormat('d MMM').format(to)}',
                leading: const PickIcon(
                  Icons.calendar_today_outlined,
                  Tone.neutral,
                ),
              ),
        ],
      ),
    ('Earlier payments', [for (final e in latest.skip(first)) row(e)]),
  ];
}

/// The periods revenue is shared for, up to [now].
List<(String, DateTime, DateTime)> _periods(DateTime now) {
  final (y, m, d) = (now.year, now.month, now.day);
  final today = DateTime(y, m, d);
  final monday = DateTime(y, m, d - (now.weekday - 1));
  DateTime from(DateTime at, int days) =>
      DateTime(at.year, at.month, at.day + days);
  return [
    ('Today', today, today),
    ('Yesterday', from(today, -1), from(today, -1)),
    ('This week', monday, today),
    ('Last week', from(monday, -7), from(monday, -1)),
    ('This month', DateTime(y, m), today),
    ('Last month', DateTime(y, m - 1), DateTime(y, m, 0)),
  ];
}

// ---- From elsewhere in the app ----------------------------------------------

/// Whether this person has the Inbox. (Read, not watched: menus ask it as
/// they open.)
bool mayShareToChat(WidgetRef ref) =>
    ref.read(availableAppTabsProvider).contains(AppTab.inbox);

/// "Share to a chat": asks which one, and for a few words to go with it.
Future<void> shareToChat(BuildContext context, SharedCard card) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final to = await pickChat(context, title: 'Share to');
  if (to == null || !context.mounted) return;
  final sent = await showAppWindow<bool>(
    context: context,
    width: WindowWidth.small,
    builder: (_) => _ShareWindow(chat: to.id, name: to.name, card: card),
  );
  if (sent != true || messenger == null || !messenger.mounted) return;
  reportSnack(
    messenger,
    'Shared with ${to.name}',
    action: SnackBarAction(
      label: 'Open',
      onPressed: () => container
          .read(pendingLinkProvider.notifier)
          .open(AppLink.chat(to.id)),
    ),
  );
}

class _ShareWindow extends ConsumerStatefulWidget {
  const _ShareWindow({
    required this.chat,
    required this.name,
    required this.card,
  });

  final int chat;
  final String name;
  final SharedCard card;

  @override
  ConsumerState<_ShareWindow> createState() => _ShareWindowState();
}

class _ShareWindowState extends ConsumerState<_ShareWindow> {
  final _words = TextEditingController();
  late final String _key = 'share-${DateTime.now().microsecondsSinceEpoch}';
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(inboxServiceProvider)
          .send(
            widget.chat,
            _words.text,
            // Pressed again after a lost answer, it isn't sent twice.
            key: _key,
            card: widget.card.link,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = describeInboxError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ChatColors.of(context);
    final base = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: c.theirsText);
    return AppWindow(
      title: 'Share to ${widget.name}',
      width: WindowWidth.small,
      main: AppButton(
        'Send',
        key: const ValueKey('share-send'),
        kind: ButtonKind.main,
        working: _sending,
        onPressed: _send,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (_, box) => ChatSharedCard(
              card: widget.card,
              width: box.maxWidth,
              soft: c.theirsSoft,
              base: base,
              small: Theme.of(context).textTheme.bodySmall!
                  .copyWith(color: c.theirsMuted),
              going: true,
            ),
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Message',
            key: const ValueKey('share-words'),
            controller: _words,
            optional: true,
            lines: 2,
            autofocus: !context.sizes.isTouch,
            error: _error,
            hint: 'Each person sees only what they may open.',
          ),
        ],
      ),
    );
  }
}
